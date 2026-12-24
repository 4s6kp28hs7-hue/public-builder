// The languages of Idle Pro in Python's page (LangRuntime.swift, CRuntime.swift). Loaded at the first Run of one of them.
// runWasm runs a WebAssembly program with WASI over the files of the folder: C/C++ programs, and the interpreters of the
// other languages (Lua, Ruby…). An interpreter gets a folder /.idle with its start-up script (boot.*) and a channel, the
// file /.idle/ch: one JSON message per line.
//   program → app   E[file, line, message]   an error the program didn't catch (marked in the editor)
//                   L{file, line, func, depth, locals, globals, stack, thread}   debugging: about to run this line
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
    const stop = this.fast || this.at(h) || this.mode === 'into' || (this.mode === 'over' && h.depth <= this.target && h.thread === this.thread)
      || (this.mode === 'out' && h.depth < this.target && h.thread === this.thread);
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
  forward(mode, d0, t0) {
    for (let j = this.pos + 1; j < this.hist.length; j++) {
      const h = this.hist[j];
      if (mode === 'into' || this.at(h) || (mode === 'over' && h.depth <= d0 && h.thread === t0) || (mode === 'out' && h.depth < d0 && h.thread === t0)) return j;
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
        const j = this.forward(mode, h.depth, h.thread);
        if (j >= 0) { this.pos = j; this.watch(); return; }
      }
      this.mode = mode;
      this.target = h.depth;
      this.thread = h.thread;      // Go: over and out stay in their goroutine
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
    const tell = function () { told = true; };
    const fds = new Map();
    try {
      await syncFiles(files, dir);
      const FS = pyodide.FS;
      const module = opts.module ? opts.module : opts.url ? await langModule(opts.url) : await WebAssembly.compile(opts.bytes || unbase64(b64));
      let mem = null, inst = null;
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
          const l = pend[fd].slice(0, i), f = fd === 2 ? opts.onErr : opts.onOut;
          const t = f ? f(l, tell) : l;
          if (t !== null) post(fd === 2 ? 'err' : 'out', t);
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
      // (top: "/" is the open folder, and the program goes to the folder of the file by itself)
      fds.set(3, { kind: 'dir', path: opts.top ? '/home/pyodide/ws' : FS.cwd(), pre: '/' });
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
      if (opts.tmp) {
        try { FS.mkdir('/idle-tmp'); } catch (e) {}
        fds.set(nextFd++, { kind: 'dir', path: '/idle-tmp', pre: '/tmp' });
      }
      for (const pre of Object.keys(opts.extra || {})) fds.set(nextFd++, { kind: 'dir', path: opts.extra[pre], pre: pre });
      const chan = new Channel(opts, opts.root === undefined ? dir : opts.root, function () { told = true; }, function () { flushOut(); });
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
      // 0, 1, 2: the terminal, unless the program put a file there (or another number for the terminal: dup)
      const stdOf = function (fd) { const f = fds.get(fd); return f ? (f.kind === 'std' ? f.fd : -1) : fd < 3 ? fd : -1; };
      const dup = function (from, to) {
        const std = stdOf(from), f = std >= 0 ? { kind: 'std', fd: std } : fds.get(from);
        if (!f) return -1;
        if (to < 0) to = nextFd++; else if (fds.has(to)) wasi.fd_close(to);
        if (to < 3) { if (pend[to]) { post(to === 2 ? 'err' : 'out', pend[to]); pend[to] = ''; } }
        if (std === to) { fds.delete(to); return to; }
        if (f.kind === 'file') { f.more = f.more || { n: 0 }; f.more.n++; }
        fds.set(to, f.kind === 'std' ? f : Object.assign({}, f));
        nextFd = Math.max(nextFd, to + 1);
        return to;
      };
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
              const std = opts.mixed && stdOf(fd) === 2 ? 1 : stdOf(fd);
              if (std === 1 || std === 2) {
                emit(std, decs[std].decode(u8().slice(p, p + l), { stream: true }));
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
              if (stdOf(fd) === 0) {
                // printf("Number: ") and then scanf: a terminal shows the question before the answer (CRuntime.swift exports fflush)
                if (inst && !inBuf.length && !stdinEOF && inst.exports.fflush) inst.exports.fflush(0);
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
          if (stdOf(fd) >= 0) return 70;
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
          if (stdOf(fd) >= 0) return 70;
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
          const f = fds.get(fd);
          if (stdOf(fd) >= 0) return 70;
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
          try { if (f.kind === 'file' && !(f.more && f.more.n-- > 0)) FS.close(f.stream); } catch (e) {}
          fds.delete(fd);
          return 0;
        },
        fd_renumber: function (a, b) { if (dup(a, b) < 0) return 8; if (a !== b && a > 2) wasi.fd_close(a); return 0; },
        fd_sync: function () { return 0; },
        fd_datasync: function () { return 0; },
        fd_advise: function () { return 0; },
        fd_allocate: function () { return 0; },
        fd_fdstat_set_flags: function () { return 0; },
        fd_fdstat_get: function (fd, p) {
          const d = dv();
          if (stdOf(fd) >= 0) {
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
          if (stdOf(fd) >= 0) { putStat(p, {}, 2); return 0; }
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
      const imports = { wasi_snapshot_preview1: new Proxy(wasi, { get: function (t, k) { return (k in t) ? t[k] : function () { return 52; }; } }), idle: { dup: dup } };
      if (opts.imports) opts.imports(imports, function () { return mem; }, function () { flushOut(); });
      inst = await WebAssembly.instantiate(module, imports);
      mem = inst.exports.memory;
      try {
        if (opts.start) opts.start(inst); else inst.exports._start();
      } catch (e) {
        if (e && e.idleExit !== undefined) { code = e.idleExit; } else { flushOut(); throw e; }
      }
      flushOut();
      if (opts.end) opts.end(code, tell);
      if (code === 134 && uncaught) post('info', 'The program stopped: an exception was thrown and no catch handled it (exit code 134)');
      else if (code !== 0 && !told) post('info', 'The program exited with code ' + code);
    } catch (e) {
      if (opts.trap && opts.trap(e, tell)) { fds.forEach(function (f) { try { if (f.kind === 'file') pyodide.FS.close(f.stream); } catch (x) {} }); collectFiles(); post('done', ''); return; }
      const m = String((e && e.message) || e).replace(/ [(]evaluating '[^']*'[)]/, '');
      let why = '';
      if (m.indexOf('nreachable') >= 0) why = ' (abort() was called, an assert failed or an exception was not caught)';
      else if (m.indexOf('ut of bounds') >= 0) why = ' (a pointer or an index outside the memory of the program)';
      else if (m.indexOf('ivision by zero') >= 0 || m.indexOf('ivide by zero') >= 0) why = ' (an integer was divided by zero)';
      else if (m.indexOf('call stack') >= 0 || m.indexOf('stack size') >= 0) why = ' (too much recursion)';
      post('err', 'Runtime error: ' + m + why);
      const at = opts.where && opts.where();          // the debugger knows the line
      if (at) post('errat', JSON.stringify([at[0], at[1], m + why]));
    }
    fds.forEach(function (f) { try { if (f.kind === 'file') pyodide.FS.close(f.stream); } catch (e) {} });
    collectFiles();
    post('done', '');
  })();
};
// --- JavaScript and TypeScript in the debugger. The program runs with runJS of the page, like with Run; before, every module
// is read with the compiler of TypeScript (it's in the app) and calls are written in its text, always on the same line:
//     $d(12)&&$s($e=>eval($e));x=f(x);                       before a statement: $d says if the debugger wants to know
//     let $f3=$i(3);try{ … }finally{$o($f3)}                 around a function: the call stack
// $w, $b and $l follow await and yield (like Wait, Back and Leave of C#). For TypeScript the text is the JavaScript made by
// tsc, and the lines are the ones of the .ts (r.maps).
class JsInstrument {
  constructor(ts, file, text, map, all, imports) {
    this.imports = imports;                  // TypeScript: what the .ts imports (jsImports)
    this.ts = ts; this.file = file; this.map = map; this.all = all;        // all: the stops of the program
    this.src = ts.createSourceFile(file, text, ts.ScriptTarget.ES2023, true, ts.ScriptKind.JS);
    this.text = text; this.edits = []; this.order = 0;
  }
  // at the same place: what closes comes first (the inner ones before), then what opens (the outer ones before)
  add(at, text, end) { this.order++; this.edits.push([at, end ? this.order - 1e9 : this.order, text]); }
  run() {
    if (this.src.parseDiagnostics && this.src.parseDiagnostics.length) return this.text;      // the page tells the error
    const f = { id: this.all.funcs++, name: '(module)', node: this.src };
    const last = this.src.statements.length ? this.src.statements[this.src.statements.length - 1].end : 0;
    if (last && !this.only(this.src.statements)) {
      this.add(this.after(this.src.statements), this.open(f, this.src.statements));
      this.list(this.src.statements, f);
      this.add(last, this.close(f), true);
    }
    this.edits.sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
    let out = '', p = 0;
    for (const e of this.edits) { out += this.text.slice(p, e[0]) + e[2]; p = e[0]; }
    return out + this.text.slice(p);
  }
  // a var with the name of a function of the same list can't go inside try { }: there the end of the function isn't told
  open(f, list) {
    const ts = this.ts, own = new Set(), vars = [];
    for (const s of list || []) {
      if (ts.isFunctionDeclaration(s) && s.name) own.add(s.name.text);
      else if (ts.isVariableStatement(s) && !(s.declarationList.flags & ts.NodeFlags.BlockScoped)) for (const d of s.declarationList.declarations) this.names(d.name, vars);
    }
    f.bare = vars.some(function (v) { return own.has(v); });
    return 'let $f' + f.id + '=$i(' + f.id + ');' + (f.bare ? '' : 'try{');
  }
  close(f) { return f.bare ? '' : ';}finally{$o($f' + f.id + ')}'; }
  only(list) { const ts = this.ts; return list.every(function (s) { return ts.isExpressionStatement(s) && ts.isStringLiteral(s.expression); }); }
  // where the statements start, after 'use strict'
  after(list) {
    let at = list.length ? this.start(list[0]) : list.pos;
    for (const s of list) { if (this.ts.isExpressionStatement(s) && this.ts.isStringLiteral(s.expression)) at = s.end; else break; }
    return at;
  }
  start(n) { return n.getStart(this.src); }
  list(l, f) {
    let first = true;
    for (const s of l) {
      if (first && this.ts.isExpressionStatement(s) && this.ts.isStringLiteral(s.expression)) continue;       // 'use strict'
      first = false;
      this.statement(s, f);
    }
  }
  names(b, out) {
    if (!b) return;
    if (this.ts.isIdentifier(b)) { if (b.text) out.push(b.text); return; }
    for (const e of b.elements || []) if (e.name) this.names(e.name, out);
  }
  // the variables that can be seen at a node: [the ones of the function, the ones of the functions around, the module's]
  visible(n, f) {
    const ts = this.ts, mine = [], outer = [], top = [], self = this, had = new Set();
    let to = mine;
    const put = function (l) { for (const x of l) if (!had.has(x)) { had.add(x); to.push(x); } };
    const block = function (list) {
      const l = [];
      for (const s of list) {
        if (ts.isVariableStatement(s)) for (const d of s.declarationList.declarations) self.names(d.name, l);
        else if (ts.isClassDeclaration(s) && s.name) l.push(s.name.text);
      }
      put(l);
    };
    // var inside the blocks of a function
    const vars = function (body) {
      const l = [];
      (function walk(x) {
        if (ts.isFunctionLike(x) || ts.isClassLike(x)) return;
        if (ts.isVariableDeclarationList(x) && !(x.flags & ts.NodeFlags.BlockScoped)) for (const d of x.declarations) self.names(d.name, l);
        ts.forEachChild(x, walk);
      })(body);
      put(l);
    };
    for (let x = n; x; x = x.parent) {
      if (ts.isSourceFile(x)) { if (f.node !== x) to = top; block(x.statements); vars2(x); break; }
      if (ts.isBlock(x)) block(x.statements);
      else if (ts.isCaseBlock(x)) for (const c of x.clauses) block(c.statements);
      else if ((ts.isForStatement(x) || ts.isForInStatement(x) || ts.isForOfStatement(x)) && x.initializer && ts.isVariableDeclarationList(x.initializer)) {
        const l = []; for (const d of x.initializer.declarations) this.names(d.name, l); put(l);
      } else if (ts.isCatchClause(x) && x.variableDeclaration) { const l = []; this.names(x.variableDeclaration.name, l); put(l); }
      else if (ts.isFunctionLike(x)) {
        const l = []; for (const p of x.parameters || []) this.names(p.name, l); put(l);
        if (x.body && ts.isBlock(x.body)) vars(x.body);
        to = outer;
      }
    }
    // the program says media, the JavaScript of tsc says voti_1.media
    const im = this.imports, alias = {};
    if (im) {
      for (const l of [mine, outer, top]) for (let i = l.length - 1; i >= 0; i--) if (im.hidden.has(l[i])) l.splice(i, 1);
      for (const n of Object.keys(im.names)) if (!had.has(n)) { to.push(n); alias[n] = im.names[n]; }
    }
    return [mine, outer, top, alias];
    function vars2(s) { for (const y of s.statements) if (!ts.isVariableStatement(y)) vars(y); }
  }
  // is there a "this" worth showing
  self(n) {
    const ts = this.ts;
    for (let x = n; x; x = x.parent) {
      if (ts.isArrowFunction(x)) continue;
      if (ts.isFunctionLike(x) || ts.isPropertyDeclaration(x) || (ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(x))) return true;
    }
    return false;
  }
  stop(n, f) {
    const js = this.src.getLineAndCharacterOfPosition(this.start(n)).line + 1;
    const v = this.visible(n, f), id = this.all.stops.length;
    this.all.stops.push({ line: this.map ? this.map[js] || js : js, file: this.file, func: f.name, locals: v[0].concat(v[1]), globals: v[2], alias: v[3], self: this.self(n) });
    return '$d(' + id + ',$f' + f.id + ')&&$s($e=>eval($e))';
  }
  statement(s, f) {
    const ts = this.ts, k = ts.SyntaxKind;
    if (ts.isBlock(s)) { this.list(s.statements, f); return; }
    if (s.kind === k.EmptyStatement || ts.isImportDeclaration(s) || ts.isExportDeclaration(s)) return;
    if (ts.isFunctionDeclaration(s)) { this.func(s); return; }
    const alone = s.parent && !ts.isBlock(s.parent) && !ts.isSourceFile(s.parent) && !ts.isCaseOrDefaultClause(s.parent) && !ts.isLabeledStatement(s.parent)
      && !(ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(s.parent));
    // a label stays next to its loop
    let at = s;
    while (at.parent && ts.isLabeledStatement(at.parent)) at = at.parent;
    if (ts.isLabeledStatement(s)) { this.statement(s.statement, f); return; }
    const outerAlone = at !== s && !ts.isBlock(at.parent) && !ts.isSourceFile(at.parent) && !ts.isCaseOrDefaultClause(at.parent);
    if (alone || outerAlone) this.add(this.start(at), '{');
    const cond = ts.isWhileStatement(s) || ts.isDoStatement(s) ? s.expression : ts.isForStatement(s) ? s.condition : null;
    const loop = ts.isWhileStatement(s) || ts.isDoStatement(s);
    if (!ts.isTryStatement(s) && !(loop && cond && cond.kind !== k.TrueKeyword)) this.add(this.start(at), this.stop(s, f) + ';');
    if (cond && cond.kind !== k.TrueKeyword) { this.add(this.start(cond), '(' + this.stop(cond, f) + ',('); this.addLate = cond; }
    if (ts.isIfStatement(s)) { this.inner(s.expression, f); this.statement(s.thenStatement, f); if (s.elseStatement) this.statement(s.elseStatement, f); }
    else if (loop) { this.inner(s.expression, f); this.statement(s.statement, f); }
    else if (ts.isForStatement(s)) { this.inner(s.initializer, f); this.inner(s.condition, f); this.inner(s.incrementor, f); this.statement(s.statement, f); }
    else if (ts.isForInStatement(s) || ts.isForOfStatement(s)) { this.inner(s.expression, f); this.statement(s.statement, f); }
    else if (ts.isSwitchStatement(s)) { this.inner(s.expression, f); for (const c of s.caseBlock.clauses) { this.inner(c.expression, f); this.list(c.statements, f); } }
    else if (ts.isTryStatement(s)) {
      this.list(s.tryBlock.statements, f);
      if (s.catchClause) this.list(s.catchClause.block.statements, f);
      if (s.finallyBlock) this.list(s.finallyBlock.statements, f);
    } else if (ts.isWithStatement(s)) { this.inner(s.expression, f); }
    else this.inner(s, f);
    if (cond && cond.kind !== k.TrueKeyword) this.add(cond.end, '))', true);
    if (alone || outerAlone) this.add(s.end, '}', true);
  }
  // the functions, classes, await and yield inside an expression
  inner(n, f) {
    if (!n) return;
    const ts = this.ts;
    if (ts.isFunctionLike(n)) { if (n.body) this.func(n); else ts.forEachChild(n, (c) => this.inner(c, f)); return; }
    if (ts.isClassLike(n)) {
      if (n.heritageClauses) for (const h of n.heritageClauses) this.inner(h, f);
      for (const m of n.members) {
        if (ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(m)) {
          const g = { id: this.all.funcs++, name: 'static ' + (n.name ? n.name.text : 'class'), node: m };
          if (m.body.statements.length) {
            this.add(this.start(m.body) + 1, this.open(g)); this.list(m.body.statements, g); this.add(m.body.end - 1, this.close(g), true);
          }
        } else if (m.name && ts.isComputedPropertyName(m.name)) { this.inner(m.name.expression, f); this.member(m); }
        else this.member(m);
      }
      return;
    }
    if (ts.isAwaitExpression(n)) {
      this.add(this.start(n), '$b($f' + f.id + ','); this.add(this.start(n.expression), ' $w($f' + f.id + ',(');
      this.inner(n.expression, f);
      this.add(n.end, ')))', true);
      return;
    }
    if (ts.isYieldExpression(n) && !n.asteriskToken) {
      this.add(this.start(n), '$b($f' + f.id + ',');
      if (n.expression) { this.add(this.start(n.expression), ' $l($f' + f.id + ',('); this.inner(n.expression, f); this.add(n.end, ')))', true); }
      else this.add(n.end, ' $l($f' + f.id + '))', true);
      return;
    }
    ts.forEachChild(n, (c) => this.inner(c, f));
  }
  member(m) { if (this.ts.isPropertyDeclaration(m)) this.inner(m.initializer, { id: -1, node: m }); else if (m.body) this.func(m); }
  title(n) {
    const ts = this.ts, src = this.src, of = function (x) { return x ? x.getText(src) : ''; };
    const p = n.parent;
    if (ts.isConstructorDeclaration(n)) return (of(p.name) || 'class') + '.constructor';
    if (n.name) {
      const own = of(n.name);
      return p && ts.isClassLike(p) && p.name ? of(p.name) + '.' + own : own;
    }
    if (p && (ts.isVariableDeclaration(p) || ts.isPropertyAssignment(p) || ts.isPropertyDeclaration(p)) && p.initializer === n) return of(p.name);
    if (p && ts.isBinaryExpression(p) && p.right === n) return of(p.left).slice(0, 40);
    return '(anonymous)';
  }
  func(n) {
    const ts = this.ts, f = { id: this.all.funcs++, name: this.title(n), node: n };
    for (const p of n.parameters) if (p.initializer) this.params(p.initializer);
    if (ts.isBlock(n.body)) {
      const l = n.body.statements;
      if (this.only(l)) return;
      this.add(this.after(l), this.open(f, l));
      this.list(l, f);
      this.add(n.body.end - 1, this.close(f), true);
      return;
    }
    // x => value
    const e = n.body;
    this.add(this.start(e), '{' + this.open(f) + this.stop(e, f) + ';return (');
    this.inner(e, f);
    this.add(e.end, ')' + this.close(f) + '}', true);
  }
  // functions given as default values of the parameters
  params(n) { if (this.ts.isFunctionLike(n) && n.body) this.func(n); else this.ts.forEachChild(n, (c) => this.params(c)); }
}

// what the debugger shows of a value
function jsShow(v, depth) {
  const t = typeof v;
  if (v === null) return 'null';
  if (t === 'string') return JSON.stringify(v.length > 300 ? v.slice(0, 300) + '…' : v);
  if (t === 'bigint') return v + 'n';
  if (t === 'function') return /^class\b/.test(Function.prototype.toString.call(v)) ? 'class ' + v.name : 'ƒ ' + (v.name || '(anonymous)');
  if (t !== 'object') return String(v);
  const kind = Object.prototype.toString.call(v).slice(8, -1), d = depth || 0;
  const many = function (it, open, close, f) {
    let s = '', i = 0;
    for (const x of it) { if (i >= 100 || s.length > 600) { s += ', …'; break; } s += (i++ ? ', ' : '') + f(x); }
    return open + s + close;
  };
  try {
    if (kind === 'Error') return v.name + ': ' + v.message;
    if (kind === 'Date') return isNaN(v) ? 'Invalid Date' : v.toISOString();
    if (kind === 'RegExp') return String(v);
    if (kind !== 'Object' && /^(Async)?Generator$/.test(kind) || kind === 'Promise' || kind === 'WeakMap' || kind === 'WeakSet') return kind;
    if (d > 2) return Array.isArray(v) ? '[…]' : '{…}';
    const in1 = function (x) { return jsShow(x, d + 1); };
    if (Array.isArray(v)) { let i = 0; return many({ [Symbol.iterator]: function () { return { next: function () { return i < v.length ? { value: v[i++], done: false } : { done: true }; } }; } }, '[', ']', in1); }
    if (ArrayBuffer.isView(v) && v.length !== undefined) return many(v, kind + ' [', ']', in1);
    if (kind === 'Map') return many(v, 'Map(' + v.size + ') {', '}', function (p) { return in1(p[0]) + ' => ' + in1(p[1]); });
    if (kind === 'Set') return many(v, 'Set(' + v.size + ') {', '}', in1);
    const p = Object.getPrototypeOf(v), c = p && p.constructor && p.constructor.name;
    return many(Object.keys(v), (c && c !== 'Object' ? c + ' ' : '') + '{', '}', function (k) {
      const g = Object.getOwnPropertyDescriptor(v, k);
      return (/^[A-Za-z_$][\w$]*$/.test(k) ? k : JSON.stringify(k)) + ': ' + (g && g.get ? '(getter)' : in1(v[k]));
    });
  } catch (e) { return kind; }
}
function jsType(v) {
  if (v === null) return 'null';
  const t = typeof v;
  if (t !== 'object') return t;
  if (Array.isArray(v)) return 'Array';
  try { const p = Object.getPrototypeOf(v); return (p && p.constructor && p.constructor.name) || 'Object'; } catch (e) { return 'Object'; }
}

// A program whose debugger is in this page (JavaScript, C, C++): the calls written in it come here. all.stops: {line, file, func…}
class PageDebug {
  constructor(conf, all) {
    this.all = all; this.dir = ''; this.next = 'go';
    this.on = true; this.fast = false; this.raw = -1; this.want = null; this.busy = false;
    this.dbg = new Debugger(conf, this);
  }
  // what Debugger needs of a channel
  path(f) { return f; }
  flush() {}
  reply(s) { this.next = s; }
  // Tells the debugger where the program is. snapshot() → the state; work(expression) → [text, failed]
  talk(snapshot, work) {
    this.busy = true; this.fast = false;
    try {
      this.dbg.line(snapshot());
      while (this.next.startsWith('eval:')) {
        const src = this.next.slice(5);
        this.next = 'go';
        const r = work(src);
        this.dbg.value([r[0], r[1], r[1] ? null : snapshot()]);
      }
      if (this.next === 'stop') { this.stopped = true; this.on = false; }
      else if (this.next.startsWith('fast:')) {
        const p = this.next.split('\t'), want = new Set(), lines = {};
        for (let i = 2; i + 1 < p.length; i += 2) lines[p[i]] = new Set(p[i + 1].split(',').map(Number));
        this.all.stops.forEach(function (s, i) { if (s && lines[s.file] && lines[s.file].has(s.line)) want.add(i); });
        this.want = want; this.raw = +p[1]; this.fast = true;
      }
      this.next = 'go';
    } finally { this.busy = false; }
  }
}

// What the calls written in a JavaScript program do
class JsDebug extends PageDebug {
  constructor(conf, all) { super(conf, all); this.root = { depth: 0, stop: -1 }; this.top = this.root; }

  hooks(w) {
    const T = this;
    w.$i = function (func) { if (!T.on || T.busy) return null; return { parent: T.top, depth: T.top.depth + 1, stop: -1, func: func, resumed: false, left: false }; };
    w.$o = function (f) { if (f && !T.busy) T.top = f.resumed ? T.root : f.parent; };
    w.$w = function (f, x) { if (f && !T.busy) T.top = f.resumed ? T.root : f.parent; return x; };
    w.$l = function (f, x) { if (f && !T.busy) { T.top = f.resumed ? T.root : f.parent; f.left = true; } return x; };
    w.$b = function (f, x) {
      if (f && !T.busy) {
        if (f.left) { f.left = false; if (T.top !== f) { f.parent = T.top; f.depth = T.top.depth + 1; f.resumed = false; } } else f.resumed = true;
        T.top = f;
      }
      return x;
    };
    w.$d = function (id, f) {
      if (T.stopped) throw { idleReported: true };
      if (!T.on || T.busy || !f) return false;
      if (f.left) { f.left = false; f.parent = T.top; f.depth = T.top.depth + 1; }
      const before = f.stop, S = T.all.stops;
      T.top = f; f.stop = id; T.here = id;
      if (T.fast && !T.want.has(id) && f.depth > T.raw) return false;
      return before < 0 || before >= id || S[before].line !== S[id].line;
    };
    w.$s = function (ev) { T.tell(ev); };
  }
  tell(ev) {
    const T = this;
    const all = this.all, here = this.here;
    this.talk(function () { return T.snapshot(ev); }, function (src) {
      try {
        let v;
        const al = all.stops[here].alias || {}, used = Object.keys(al).filter(function (n) { return new RegExp('(^|[^\\w$.])' + n.replace(/\$/g, '\\$') + '(?![\\w$])').test(src); });
        const given = used.length ? 'const ' + used.map(function (n) { return n + '=' + al[n]; }).join(',') + ';' : '';
        try { v = ev(given ? '(()=>{' + given + 'return (' + src + '\n)})()' : '(' + src + '\n)'); } catch (e) { if (!e || e.name !== 'SyntaxError') throw e; v = ev(given ? '{' + given + src + '\n}' : src); }
        return [jsShow(v), false];
      } catch (e) { return [e && e.name ? e.name + ': ' + e.message : jsShow(e), true]; }
    });
    if (this.stopped) throw { idleReported: true };
  }
  snapshot(ev) {
    const s = this.all.stops[this.here], T = this;
    const read = function (list) {
      const l = [];
      for (const n of list) {
        // a let or const that isn't there yet can't be read
        try { const al = s.alias && s.alias[n], v = ev(al || n); if (al && v === undefined) continue; l.push([n, v === undefined ? '' : jsType(v), jsShow(v)]); } catch (e) {}
        if (l.length >= 80) break;
      }
      return l;
    };
    const locals = [];
    if (s.self) {
      try {
        const me = ev('this');
        if (me && typeof me === 'object' && !(me.window === me)) {
          locals.push(['this', jsType(me), jsShow(me)]);
          for (const k of Object.keys(me).slice(0, 40)) {
            const g = Object.getOwnPropertyDescriptor(me, k);
            if (g && !g.get) locals.push(['this.' + k, jsType(g.value), jsShow(g.value)]);
          }
        }
      } catch (e) {}
    }
    const stack = [];
    for (let f = T.top; f.parent && stack.length < 100; f = f.parent) { const x = T.all.stops[f.stop]; if (x) stack.push([x.func, x.line, x.file]); }
    return { file: s.file, line: s.line, func: s.func, depth: T.top.depth, raw: T.top.depth, thread: 0, locals: locals.concat(read(s.locals)), globals: read(s.globals), stack: stack };
  }
}

function pageScript(url) {
  return new Promise(function (ok, no) {
    const s = document.createElement('script');
    s.src = url; s.onload = ok; s.onerror = function () { no(new Error("the TypeScript compiler couldn't be loaded")); };
    document.head.appendChild(s);
  });
}

// The names a .ts file imports and what they are in its JavaScript: {names: {media: 'voti_1.media'}, hidden: voti_1…}
function jsImports(ts, file, text, js) {
  const mods = {}, names = {}, hidden = new Set();
  let m;
  const re = /^(?:const|var|let) ([\w$]+_\d+) = (?:__import\w+\()?require\((["'])(.*?)\2\)/gm;
  while ((m = re.exec(js))) { hidden.add(m[1]); (mods[m[3]] = mods[m[3]] || []).push(m[1]); }
  for (const h of js.matchAll(/^var (__\w+) = \(this && this\.\1\)/gm)) hidden.add(h[1]);        // what tsc adds: __importStar…
  if (!hidden.size) return null;
  const src = ts.createSourceFile(file, text, ts.ScriptTarget.ES2023, false, /x$/.test(file) ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  for (const s of src.statements) {
    if (!ts.isImportDeclaration(s) || !s.importClause || s.importClause.isTypeOnly) continue;
    const c = s.importClause, l = mods[s.moduleSpecifier.text], v = l && (l.length > 1 ? l.shift() : l[0]);
    if (!v) continue;
    if (c.name) names[c.name.text] = v + '.default';
    if (c.namedBindings && c.namedBindings.elements) for (const e of c.namedBindings.elements) if (!e.isTypeOnly) names[e.name.text] = v + '[' + JSON.stringify((e.propertyName || e.name).text) + ']';
  }
  return { names: names, hidden: hidden };
}

// Debug on a .js or a .ts file. entry: its path in the open folder
async function debugJS(files, dir, o) {
  if (!window.idleTS) await pageScript((window.IDLE_TS_BASE || 'pyapp://localhost/ts/') + 'host.js');
  await window.idleTS.load(window.IDLE_TS_BASE ? window.IDLE_TS_BASE + 'typescript.tar.gz' : undefined);
  const entry = dir ? dir + '/' + o.file : o.file, map = JSON.parse(files), all = { stops: [], funcs: 0 };
  const dbg = new JsDebug(o.debug, all);
  const extra = {
    entry: entry, modules: {}, maps: {},
    prepare: function (p, text) {
      if (p.endsWith('.json')) return text;
      const im = window.idleTS.isTS(p) && map[p] !== undefined ? jsImports(window.ts, p, map[p], text) : null;
      return new JsInstrument(window.ts, p, text, extra.maps[p], all, im).run();
    },
    enter: function (w) { dbg.hooks(w); },
    // the code asked for by "stop": what still waits (timers, promises) doesn't start
    over: function () { return !!dbg.stopped; }
  };
  if (window.idleTS.isTS(entry)) {
    window.runTS(files, dir, entry, o.file, extra);
    return;
  }
  extra.modules[entry] = map[entry] || '';
  window.runJS(map[entry] || '', files, dir, o.file, extra);
}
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
    if (calls) {
      // a deep recursion: WebKit compiles the method well only after many turns, and until then every call takes 850 bytes of
      // the 1 MB there is (1200 calls). These empty turns, and a few milliseconds to compile, make them 14,000
      const go = o.label(), turn = o.label();
      o.rt('deep', '()Z').jump(153, go);
      o.str(title).str(c.source || '?').num(lines.get(0) || 1).rt('hot', '(Ljava/lang/String;Ljava/lang/String;I)V');
      o.put(turn).rt('turn', '()Z').jump(154, turn).rt('rest', '()V').put(go);
      o.rt('depth', '()I').store('I', DP);
    }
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
    let used = false, saved = null, deepest = null;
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
      hot: function (title, file, line) { deepest = [title, file, line]; },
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
      if (deepest && /StackOverflow/.test(why)) {
        post('err', '\tat ' + deepest[0] + '(' + deepest[1] + ':' + deepest[2] + ')');
        post('errat', JSON.stringify([chan.path(deepest[1]), deepest[2], why]));
      }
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
// --- C#: .NET 10 (the @live-codes/blazor-wasm package: the runtime of Microsoft with all its libraries) and Roslyn, the
// official compiler. cs.bin (tools/langs/cs) has Roslyn 5, two libraries of .NET with small changes, and idlecs.dll, which
// compiles and runs the programs and is their debugger. .NET starts once and stays for the next programs.
let csNet = null;
const CS_SKIP = /^(BlazorRunner|Microsoft\.(AspNetCore|Extensions|JSInterop|CodeAnalysis)|System\.Private\.CoreLib|System\.Console)\b/;

// The files of the npm package that are needed: name without the code → bytes
async function csPackage(url) {
  const s = await goStream(url), out = {}, dec = new TextDecoder();
  for (;;) {
    let h;
    try { h = await s.take(512); } catch (e) { break; }
    if (!h[0]) break;
    const text = function (a, n) { return dec.decode(h.subarray(a, a + n)).replace(/\0.*$/s, ''); };
    const size = parseInt(text(124, 12), 8) || 0, name = (text(345, 155) ? text(345, 155) + '/' : '') + text(0, 100), all = Math.ceil(size / 512) * 512;
    const m = /^package\/_framework\/(.+?)(\.[a-z0-9]{10})?\.(wasm|js|dat)$/.exec(name);
    if (m && m[1].indexOf('/') < 0 && !CS_SKIP.test(m[1]) && (m[3] !== 'dat' || m[1] === 'icudt_EFIGS')) out[m[1] + '.' + m[3]] = (await s.take(all)).subarray(0, size);
    else await s.skip(all);
  }
  s.close();
  return out;
}

async function csStart(base) {
  const s = await goStream(base + 'cs.bin');
  const index = JSON.parse(new TextDecoder().decode(await s.take(goNumber(await s.take(4), 0)))), mine = {};
  for (const e of index) mine[e[0]] = await s.take(e[1]);
  s.close();
  const pack = await csPackage(base + 'csharp/net.tgz');
  const script = function (t) { return URL.createObjectURL(new Blob([t.replaceAll('import.meta.url', '"https://idle.invalid/net/x.js"')], { type: 'text/javascript' })); };
  const text = function (n) { if (!pack[n]) throw new Error('the package of .NET is damaged (' + n + ')'); return new TextDecoder().decode(pack[n]); };
  const native = script(text('dotnet.native.js')), runtime = script(text('dotnet.runtime.js')), urls = [native, runtime];
  const asset = function (n) { return { virtualPath: n, name: n }; };
  const names = Object.keys(pack).filter(function (n) { return /\.wasm$/.test(n) && n !== 'dotnet.native.wasm' && n !== 'System.Runtime.InteropServices.JavaScript.wasm'; });
  const dlls = Object.keys(mine).filter(function (n) { return n !== 'System.Private.CoreLib.dll'; });
  const config = {
    mainAssemblyName: 'idlecs', globalizationMode: 'sharded', debugLevel: 0,
    resources: {
      hash: 'idle', jsModuleNative: [{ name: 'native.js' }], jsModuleRuntime: [{ name: 'runtime.js' }], wasmNative: [{ name: 'dotnet.native.wasm' }], icu: [asset('icudt_EFIGS.dat')],
      coreAssembly: [asset('System.Private.CoreLib.dll'), asset('System.Runtime.InteropServices.JavaScript.wasm')], assembly: names.concat(dlls).map(asset)
    },
    runtimeConfig: { runtimeOptions: { configProperties: { 'System.Text.Json.JsonSerializer.IsReflectionEnabledByDefault': true, 'System.Diagnostics.StackTrace.IsSupported': true, 'System.Runtime.Serialization.EnableUnsafeBinaryFormatterSerialization': false } } }
  };
  let main = text('dotnet.js');
  const a = main.indexOf('/*json-start*/'), b = main.indexOf('/*json-end*/');
  if (a < 0 || b < 0) throw new Error('the package of .NET is not the expected one');
  main = script(main.slice(0, a) + JSON.stringify(config) + main.slice(b));
  urls.push(main);
  const net = { said: [], io: null };
  const say = function () { if (net.said.length < 400) net.said.push(Array.from(arguments).join(' ')); };
  const { dotnet } = await import(main);
  const api = await dotnet.withModuleConfig({ print: say, printErr: say, onAbort: say }).withResourceLoader(function (type, name) {
    if (name === 'native.js') return native;
    if (name === 'runtime.js') return runtime;
    const d = mine[name] || pack[name];
    return Promise.resolve(new Response(d, { status: 200, headers: { 'Content-Type': /\.wasm$/.test(name) && name.indexOf('dotnet.') === 0 ? 'application/wasm' : 'application/octet-stream' } }));
  }).create();
  urls.forEach(function (u) { URL.revokeObjectURL(u); });
  const io = {};
  ['out', 'ask', 'chan', 'read', 'write', 'remove'].forEach(function (k) { io[k] = function (x, y) { return net.io[k](x, y); }; });
  api.setModuleImports('idle', io);
  const host = (await api.getAssemblyExports('idlecs')).IdleCS.Host;
  host.Libraries(names.concat(dlls, ['System.Private.CoreLib.dll', 'System.Runtime.InteropServices.JavaScript.wasm']).map(function (n) { return n.replace(/\.\w+$/, ''); }).filter(function (n) { return !/^Microsoft\.CodeAnalysis/.test(n); }).join(' '));
  net.run = host.Run;
  net.pending = host.Pending();
  net.dropped = host.Dropped;
  net.heap = function () { return api.localHeapViewU8(); };
  return net;
}

// dotnet run, dotnet build (only the errors), csi. o: {file, args, debug, check, repl}
async function runCSharp(files, dir, o, base) {
  const NL = '\n', FS = pyodide.FS, WS = '/home/pyodide/ws/', all = JSON.parse(files), pend = ['', '', ''];
  let told = false;
  if (o.mode === 'new') { await csNew(files, dir, o, all); return; }
  if (!csNet) {
    post('info', 'Starting .NET…');
    csNet = await csStart(base);
  }
  await syncFiles(files, dir);
  const list = [];
  (function walk(d) {
    for (const n of FS.readdir(WS + d)) {
      if (n === '.' || n === '..') continue;
      const p = d + n, st = FS.stat(WS + p);
      if (FS.isDir(st.mode)) { list.push(p + '/'); walk(p + '/'); } else if (st.size < 50000000) list.push(p);
    }
  })('');
  const emit = function (kind, text) {
    if (kind === 3) { flush(); post('info', text); return; }
    if (kind === 2 && pend[1]) { post('out', pend[1]); pend[1] = ''; }
    const l = (pend[kind] + text).split(NL);
    pend[kind] = l.pop();
    for (const x of l) post(kind === 2 ? 'err' : 'out', x.replace(/\r$/, ''));
  };
  const flush = function () { for (const k of [1, 2]) if (pend[k]) { post(k === 2 ? 'err' : 'out', pend[k]); pend[k] = ''; } };
  const chan = new Channel({ debug: o.debug }, '', function () { told = true; }, flush);
  csNet.said.length = 0;
  csNet.io = {
    out: emit,
    ask: function () {
      if (pend[2]) { post('err', pend[2]); pend[2] = ''; }
      const shown = pend[1];
      pend[1] = '';
      const r = prompt(shown);
      if (r === null || r === undefined) { if (shown) post('out', shown); return null; }
      post('out', shown + r);
      return r;
    },
    chan: function (m) { chan.out = new Uint8Array(0); chan.line(m); return new TextDecoder().decode(chan.out).replace(/\n$/, ''); },
    read: function (p) { return FS.readFile(WS + p); },
    write: function (p, d) { FS.mkdirTree(WS + p.replace(/[^/]*$/, '')); FS.writeFile(WS + p, d); },
    remove: function (p) { try { FS.unlink(WS + p); } catch (e) {} }
  };
  const src = {};
  for (const f of Object.keys(all)) if (/\.(cs|csproj)$/.test(f) && typeof all[f] === 'string') src[f] = all[f];
  try {
    const code = csNet.run(JSON.stringify({ files: src, all: list, dir: dir, file: o.file || '', args: o.args || [], debug: !!o.debug, check: !!o.check, repl: !!o.repl }));
    flush();
    window.idleStops = csNet.dropped();
    if (code && !told) post('info', 'The program exited with code ' + code);
  } catch (e) {
    // .NET itself has stopped: too much recursion, or no more memory. The next program starts another one
    const net = csNet, said = net.said.join(NL);
    csNet = null;
    try {
      const h = net.heap(), n = new Int32Array(h.buffer, net.pending, 2);
      if (n[0] > 0 && n[0] <= 16384) emit(n[1], new TextDecoder('utf-16le').decode(h.slice(net.pending + 8, net.pending + 8 + n[0] * 2)));
    } catch (x) {}
    flush();
    if (/StackOverflowException|call stack size/i.test(said + e)) {
      const calls = said.split(NL).map(function (l) { return /^\s*at (.+?) \(/.exec(l); }).filter(function (m) { return m && !/IdleCS|System\./.test(m[1]); }).map(function (m) { return m[1]; });
      const name = calls.length ? (/g__(\w+)\|/.exec(calls[0]) || /([\w]+)(?:<.*>)?$/.exec(calls[0].replace(/\$.*$/, '')) || [])[1] : '';
      post('err', 'Stack overflow.' + (name ? ' ' + name + ' calls itself too many times (or without an end).' : ''));
      const at = name && new RegExp('(?:^|[\\w>\\]?)]\\s+)' + name + '\\s*(?:<[^>]*>)?\\s*\\([^;]*$');
      search: for (const f of name ? [(dir ? dir + '/' : '') + o.file].concat(Object.keys(src)) : []) {
        const lines = (src[f] || '').split(NL);
        for (let i = 0; i < lines.length; i++) if (at.test(lines[i].replace(/=>.*$/, '').replace(/\{.*$/, '')) && !/^\s*(return|await|else|new)\b/.test(lines[i])) { post('errat', JSON.stringify([f, i + 1, 'Stack overflow'])); break search; }
      }
    } else if (/OutOfMemory|out of memory|memory access/i.test(said + e)) post('err', 'The program used too much memory.');
    else post('err', 'Runtime error: ' + String((e && e.message) || e) + (said ? NL + said.slice(-600) : ''));
  }
  csNet && (csNet.io = null);
  collectFiles();
  post('done', '');
}

// dotnet new console: Program.cs and the project
async function csNew(files, dir, o, all) {
  const home = dir ? dir + '/' : '', name = (o.name || dir.replace(/^.*\//, '') || 'App').replace(/[^\w.-]/g, '_'), at = o.name && o.folder ? home + o.name + '/' : home;
  await syncFiles(files, dir);
  if (Object.keys(all).some(function (f) { return f.startsWith(at) && f.slice(at.length).indexOf('/') < 0 && /(\.csproj|^Program\.cs)$/.test(f.slice(at.length)); })) post('err', 'dotnet new: there is already a C# project here');
  else {
    pyodide.FS.mkdirTree('/home/pyodide/ws/' + at);
    pyodide.FS.writeFile('/home/pyodide/ws/' + at + name + '.csproj', '<Project Sdk="Microsoft.NET.Sdk">\n\n  <PropertyGroup>\n    <OutputType>Exe</OutputType>\n    <TargetFramework>net10.0</TargetFramework>\n    <ImplicitUsings>enable</ImplicitUsings>\n    <Nullable>enable</Nullable>\n  </PropertyGroup>\n\n</Project>\n');
    pyodide.FS.writeFile('/home/pyodide/ws/' + at + 'Program.cs', 'Console.WriteLine("Hello, World!");\n');
    collectFiles();
    post('out', 'The template "Console App" was created successfully.');
  }
  post('done', '');
}

// --- Perl: perl.bin (tools/langs/perl) is the official perl and its library. "/" is the open folder and the program starts in
// the folder of its file. boot.pl is the debugger and the interactive mode.
let perlKit = null;
async function perlStart(base) {
  if (!perlKit) {
    const s = await goStream(base + 'perl.bin');
    const index = JSON.parse(new TextDecoder().decode(await s.take(goNumber(await s.take(4), 0)))), FS = pyodide.FS;
    for (const e of index) {
      const b = await s.take(e[1]);
      if (e[0] === 'perl.wasm') { perlKit = await WebAssembly.compile(b); continue; }
      const p = '/idle-perl/' + e[0];
      FS.mkdirTree(p.replace(/\/[^/]*$/, ''));
      FS.writeFile(p, b, { canOwn: true });
    }
    s.close();
  }
  try { pyodide.FS.mkdir('/idle-dev'); } catch (e) {}
  pyodide.FS.writeFile('/idle-dev/null', '');
  return perlKit;
}
// The hour of this iPad: "offset;when:offset…" from 1970 to 2040, and the names of the two hours
function zones() {
  const off = function (t) { return -new Date(t * 1000).getTimezoneOffset() * 60; }, l = [String(off(0))], end = 2208988800;
  for (let t = 0, now = off(0); t < end;) {
    const n = t + 30 * 86400;
    if (off(n) !== now) { let a = t, b = n; while (b - a > 60) { const m = Math.floor((a + b) / 2); if (off(m) === now) a = m; else b = m; } const at = Math.ceil(a / 60) * 60; now = off(n); l.push((off(at) === now ? at : at + 60) + ':' + now); }
    t = n;
  }
  const y = new Date().getFullYear(), name = function (d) {
    const s = { 60: 'CET', 120: 'CEST' }, o = -d.getTimezoneOffset(), z = Intl.DateTimeFormat('en-US', { timeZoneName: 'short' }).formatToParts(d).find(function (x) { return x.type === 'timeZoneName'; });
    const t = (z && z.value) || 'UTC';
    if (/^[A-Z]{2,5}$/.test(t)) return t;
    if (/^Europe\//.test(Intl.DateTimeFormat().resolvedOptions().timeZone || '') && s[o]) return s[o];
    return t.replace(':', '');
  };
  const a = new Date(y, 0, 1), b = new Date(y, 6, 1), std = a.getTimezoneOffset() >= b.getTimezoneOffset() ? a : b, sum = std === a ? b : a;
  return [l.join(';'), name(std) + ',' + name(sum)];
}
async function runPerl(files, dir, o, base) {
  const module = await perlStart(base), all = JSON.parse(files), full = o.file ? (dir ? dir + '/' + o.file : o.file) : '';
  const real = function (f) {
    const l = [];
    for (const x of (f.startsWith('/') ? f : dir + '/' + f).split('/')) { if (x === '..') l.pop(); else if (x && x !== '.') l.push(x); }
    return l.join('/');
  };
  const z = zones(), said = [];
  const argv = ['perl', '-I/perl'];
  if (o.debug) argv.push('-d');
  if (o.check) argv.push('-c');
  for (const f of o.flags || []) argv.push(f);
  if (o.code) argv.push('-e', o.code); else argv.push(o.repl ? '/.idle/boot.pl' : o.file);
  window.runWasm('', files, dir, 'perl', o.args || [], {
    module: module, top: true, root: '', tmp: true, kit: { 'boot.pl': await kitText('boot.pl') }, extra: { '/perl': '/idle-perl', '/dev': '/idle-dev' }, debug: o.debug, argv: argv,
    env: { IDLE_DIR: '/' + dir, IDLE_TZ: z[0], IDLE_TZN: z[1], PERL5DB: "BEGIN { require '/.idle/boot.pl' }", HOME: '/', USER: 'idle', TMPDIR: '/tmp', PATH: '/bin', PERL_HASH_SEED: '' },
    onErr: function (l) { if (said.length < 4000) said.push(l); l = l.replace(/ \(@INC entries checked: [^)]*\)/, ''); return l.replace(/ at \/\.idle\/boot\.pl line \d+\.$/, ''); },
    end: function (code, tell) {
      if (!code || o.repl) return;
      // the message of perl: "… at file line N." The first one for errors of the compiler, the last for a die
      const re = /^(.*?) at (\S.*?) line (\d+)(?:[.,]|$)/, hits = [];
      said.forEach(function (l) { const m = re.exec(l); if (m && all[real(m[2])] !== undefined && !/^\s/.test(l)) hits.push(m); });
      const text = said.join('\n'), first = /compilation errors|had too many errors|^Can't locate .* in @INC/m.test(text), h = first ? hits[0] : hits[hits.length - 1];
      if (h) { tell(); post('errat', JSON.stringify([real(h[2]), +h[3], h[1].replace(/ \(you may need to install.*$/, '')])); }
      const lost = /^Can't locate (\S+\.pm) in @INC/m.exec(text);
      if (lost) {
        const at = Object.keys(all).find(function (f) { return f === lost[1] || f.endsWith('/' + lost[1]); });
        if (at) { let d = at.slice(0, -lost[1].length).replace(/\/$/, ''); const from = dir ? dir.split('/') : [], to = d ? d.split('/') : []; while (from.length && from[0] === to[0]) { from.shift(); to.shift(); } d = from.map(function () { return '..'; }).concat(to).join('/') || '.';
          post('info', lost[1] + ' is in the folder: perl finds it with   use lib \'' + d + '\';   before the use'); }
        else post('info', 'Modules of CPAN can\'t be installed here: only the ones that come with perl, and the ones in the folder (use lib).');
      }
    }
  });
}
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

// --- PHP: php.wasm (tools/langs/php) is the official PHP with idle.c, which is also the debugger. "/" is the open folder, and the
// program starts in the folder of its file, so require __DIR__ . '/../x.php' works too
function runPHP(files, dir, o, base) {
  const all = JSON.parse(files), full = o.file ? (dir ? dir + '/' + o.file : o.file) : '';
  if (full && all[full] === undefined) throw new Error('file not found: ' + full);
  if (full && !/<\?(php|=)/i.test(all[full])) post('info', 'There is no <?php in this file, so PHP prints it as it is: the code goes after <?php');
  const place = /(^|\s|\()\/((?:[^\s:()]|\\ )+\.\w+)(?=[:(]| on line |$)/g;
  // o.check: php -l, o.code: php -r
  const args = o.repl ? [] : [o.code || '/' + full].concat(o.args || []);
  window.runWasm('', files, dir, 'php', [], {
    url: base + 'php.wasm.gz', kit: {}, tmp: true, top: true, root: '', debug: o.debug, argv: ['php'].concat(args),
    env: { IDLE_JOB: o.code ? 'line' : o.check ? 'lint' : '', IDLE_DEBUG: o.debug ? '1' : '', IDLE_DIR: '/' + dir, IDLE_ZONE: Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC', HOME: '/', USER: 'idle', TMPDIR: '/tmp', IDLE_INI: o.ini || '' },
    // the files as they're called in the app: without the first /
    onErr: function (l) {
      const n = /^#(\d+) /.exec(l);                 // too much recursion: not the whole stack
      if (n && +n[1] >= 20) return +n[1] === 20 ? '  …' : null;
      return l.replace(place, function (m, a, f) { return all[f] === undefined ? m : a + f; });
    }
  });
}

const kits = new Map();
async function kitText(f) {
  if (!kits.has(f)) kits.set(f, new TextDecoder().decode(await bytesOf((window.IDLE_LANG_BASE || 'pyapp://localhost/lang/') + f)));
  return kits.get(f);
}

// Runs a file of a language. o: {lang, file (its name in its folder), args, debug: {bps, first} or null, repl}
window.runLang = async function (files, dir, o) {
  const base = window.IDLE_LANG_BASE || 'pyapp://localhost/lang/';
  try {
    if (o.lang === 'javascript') {
      await debugJS(files, dir, o);
    } else if (o.lang === 'lua') {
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
    } else if (o.lang === 'go') {
      await runGo(files, dir, o, base);
    } else if (o.lang === 'php') {
      runPHP(files, dir, o, base);
    } else if (o.lang === 'perl') {
      await runPerl(files, dir, o, base);
    } else if (o.lang === 'r') {
      await runR(files, dir, o, base);
    } else if (o.lang === 'zig') {
      await runZig(files, dir, o, base);
    } else if (o.lang === 'csharp') {
      await runCSharp(files, dir, o, base);
    } else throw new Error('unknown language ' + o.lang);
  } catch (e) {
    post('err', 'Runtime error: ' + String((e && e.message) || e));
    post('done', '');
  }
};
})();
