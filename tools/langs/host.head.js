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

