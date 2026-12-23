// The languages of Idle Pro in Python's page (LangRuntime.swift, CRuntime.swift). Loaded at the first Run of one of them.
// runWasm runs a WebAssembly program with WASI over the files of the folder: C/C++ programs, and the interpreters of the
// other languages (Lua, Ruby…). An interpreter gets a folder /.idle with its start-up script (boot.*) and a channel, the
// file /.idle/ch: one JSON message per line.
//   program → app   E[file, line, message]   an error the program didn't catch (marked in the editor)
//                   L{file, line, func, depth, locals, globals, stack}   debugging: about to run this line
//                   V[text, failed, snapshot or null]   the value of an expression asked with eval:
//   app → program   go · stop · eval:<expression>   (after every L and V)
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
    this.hist = [];
    this.watches = [];
    this.asking = null;
  }
  at(h) { const s = this.bps[h.file]; return !!s && s.has(h.line); }
  line(h) {
    h.file = this.chan.path(h.file);
    this.hist.push(h);
    if (this.hist.length > HISTORY) this.hist.splice(0, 500);
    const stop = this.at(h) || this.mode === 'into' || (this.mode === 'over' && h.depth <= this.target)
      || (this.mode === 'out' && h.depth < this.target);
    if (!stop) { this.chan.reply('go'); return; }
    this.chan.flush();
    this.pos = this.hist.length - 1;
    this.ev = null;
    this.watch();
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
    if (v[2]) { v[2].file = this.chan.path(v[2].file); this.hist[this.hist.length - 1] = v[2]; }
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
    } else throw new Error('unknown language ' + o.lang);
  } catch (e) {
    post('err', 'Runtime error: ' + String((e && e.message) || e));
    post('done', '');
  }
};
})();
